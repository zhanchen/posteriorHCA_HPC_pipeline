# Phase 2E — Code Simplification and HPC Configuration Cleanup

**Baseline:** `2f71f323213926c11e5a7fab31004d98b837a47a`  
**Scope:** Static code revision only. No `tar_make()`, Slurm submission, Stan/brmDE fitting, or pilot campaign was run.  
**Static verification:** R parse of active scripts; isolated `--preflight` graph generation under `NEW_CELL_TYPE_V2A_PHASE2E_STATIC` (does not overwrite V2A / Phase 2C stores).

---

## A. Summary of changes

1. **Configuration boundary.** Site YAML now holds HPC/campaign paths, Slurm script ingredients, controller resources, watchdog, and optional pilot `gene_list`. Scientific settings (formula, priors, MCMC, abundance thresholds, healthy-only filter, offset convention) are defined directly in `dynamic_tar_script.R`.
2. **Removed Phoenix hardcodes from shared code.** No legacy H5AD / pipeline-root fallback when `.pipeline_cfg` is absent. `get_brms_tar()` requires `store` or `POSTERIOR_HCA_OUTPUT_ROOT`. `edit_covariates()` resolves the disease CSV via `DISEASE_GROUPS_FURTHER_CSV` / `POSTERIOR_HCA_PIPELINE_ROOT` / relative `config/resources/` only.
3. **Thin config loader.** `load_pipeline_config.R` reads YAML once, resolves paths, builds Slurm script lines, retains Phoenix crew host selection, and fixes pilot detection so an empty `pilot:` block does not mark production as pilot.
4. **Inline statistical specification.** Abundance/dispersion formulas, ZINB family, priors, and MCMC settings live in `estimates_chunk`. `functions/model_spec.R` deleted (`sanitize_se_colnames` inlined in the pipeline script).
5. **Removed incomplete empirical dispersion pathway** and all `use_dispersion_prior` wiring.
6. **Three controllers only.** `elastic_big_30_cores` removed from pipeline, defaults, and configs. `elastic_big_mem` worker default/production cap reduced to 4.
7. **Simpler `feature_df` and preprocessing.** Optional `gene_list` intersect only; `gene_limit` removed. Population logging / duplicate `.abundant` filter / dispersion block removed from `pseudobulk_sample`.
8. **Reference SE upgrade.** `reference_scale` is a one-column in-memory `SummarizedExperiment` with full raw counts, modelling-universe flag, TMM/offset metadata, and RDS export for posteriorHCA loaders.
9. **Adjustment contract.** `offset_reference` is required (no `%||% 0`). Sample alignment prefers `fit$data$pseudobulk_id` only (no positional fallback).
10. **Experimental age contrast** moved to `scripts/experimental/age_associated_contrast.R`.

---

## B. Configuration boundary

### Remaining YAML / environment parameters

| Setting | Where |
|---|---|
| Input H5AD | `input.h5ad` |
| Output root / version prefix | `output.root`, `output.version_prefix` |
| Pipeline root | `pipeline_root` or driver location / `POSTERIOR_HCA_PIPELINE_ROOT` |
| Manifest | `manifest` |
| Slurm account / partition / extra lines | `slurm.*` |
| R activation + CmdStan path | `r_env.*` (activation folded into controller `script_lines`) |
| Controller workers / CPU / memory / time / idle | `controllers.elastic_*` |
| Targets cue / store / use_crew | `targets.*` |
| Watchdog | `watchdog.*` |
| Optional pilot gene list / cell type | `pilot.gene_list`, `pilot.cell_type` |
| Crew listen host override | env `POSTERIOR_HCA_CREW_HOST` |
| Disease CSV override | env `DISEASE_GROUPS_FURTHER_CSV` |

### Scientific settings now in pipeline code (`dynamic_tar_script.R`)

Healthy-only filter; detection-rate sample filter; CPM 60 / proportion 0.7; mean-library-size reference (2000-gene subset, seed 1); TMMwsp; `offset = log(effective_library_size)`; abundance formula; `formula_dispersion = ~ 1`; ZINB; priors (scale 1.4, df 3); MCMC (2 / 400 / 500); `fitting_cores <- 8L`; `error = "continue"`; `tar_cue(mode = "never")`.

### Removed duplication / defaults

- Phoenix absolute-path fallback block in `dynamic_tar_script.R`
- YAML `model.*` (chains, cores, warmup, sampling, priors, dispersion flag, family)
- `gene_limit`
- `controller_defaults()` / `merge_controller()` and `elastic_big_30_cores`
- Helper path map rebuilt in both loader and `batch_run.R`
- `default_mcmc()` / formula exports in `model_spec.R`
- Incomplete dispersion-prior preprocess + substitution variables

---

## C. HPC controller usage

| Controller | Targets |
|---|---|
| `elastic_mini` | `hypothesis_age_monotonic_and_adjust_tissue`, `hypothesis_sex_differ_at_decades`, `adjust_age` |
| `elastic_multi_cores` | `estimates_chunk` (`cpus_per_task` must match `fitting_cores <- 8L`) |
| `elastic_big_mem` | `pseudobulk_sample` (workers capped at 4 in production YAML) |

### Removed `elastic_big_30_cores` references

Removed from `dynamic_tar_script.R`, `load_pipeline_config.R` defaults, and all `config/*.yml`. Loader warns if a stale config still defines it.

---

## D. Code simplification

| File | Before (2f71f32) | After | Notes |
|---|---:|---:|---|
| `dynamic_tar_script.R` | 720 | 671 | Net modest; large internal rewrite (not a move-elsewhere) |
| `batch_run.R` | 270 | 243 | Dropped helper re-resolution |
| `functions/load_pipeline_config.R` | 318 | 236 | Thin YAML + essentials |
| `functions/model_spec.R` | 54 | **deleted** | Formula/MCMC inlined; sanitize local |
| `functions/adjust_expression.R` | 237 | 176 | Required offset; experimental contrast relocated |
| `functions/contrast_utils.R` | 200 | 188 | `align_sample_ids` simplified |
| `functions/get_brms_tar.R` | 74 | 83 | Explicit store API; NA-safe gene index |

Repo diffstat vs baseline: **16 files, −875 / +484** (excluding untracked `.tmp/` and new experimental script).

Genuine simplification: thinner config, fewer controllers, inline science knobs, smaller adjustment/alignment surface. Relocated (not deleted science): `age_associated_contrast` → `scripts/experimental/`.

---

## E. Reference sample

`reference_scale` is a **gene × 1** `SummarizedExperiment`:

- **Assays:** `counts` = full gene-universe raw counts (in-memory matrix); optional `counts_scaled` with **NA outside modelling genes** (only modelling genes were TMMwsp-normalised).
- **rowData:** original annotations + `in_modelling_universe`.
- **colData:** full sample metadata after harmonisation/normalisation, including `multiplier`, `effective_library_size`, `offset = log(effective_library_size)`, plus selection diagnostics (`reference_libsize_subset`, percentile, seed, method), `raw_library_size_full_genes`, `normalisation_method`, `atlas_version`.
- **metadata:** cell type, selection method, modelling gene IDs, offset convention, note on `counts_scaled`.
- **Persistence:** `saveRDS` under the campaign store as `reference_sample_<cell_type>.rds` (Nectar-style one-sample SE with `counts`).

**posteriorHCA compatibility:** package `parse_reference_object` / `reference_counts_vector` expect a one-library object with assay `counts`. The exported SE satisfies that contract. Extra assays/metadata are additive.

Selection method unchanged: closest to mean library size on a seed-1 2000-gene subset **before** abundance filtering; modelling effective library size uses the filtered gene universe.

---

## F. Human review guide

| Concern | File | Location (approx.) |
|---|---|---|
| HPC paths / Slurm / activation | `config/phoenix.yml` (or site YAML) | `input`, `output`, `slurm`, `r_env` |
| Controller resources | `config/phoenix.yml` → `controllers` | also defaults filled in `dynamic_tar_script.R` ~L50–75 |
| Gene selection (pilot) | site YAML `pilot.gene_list` | consumed ~L439–446 in `dynamic_tar_script.R` |
| Abundance filtering | `dynamic_tar_script.R` | `keep_abundant(... minimum_count_per_million = 60, minimum_proportion = 0.7)` ~L299 |
| Reference selection | `dynamic_tar_script.R` | ~L260–275 |
| Offset calculation | `dynamic_tar_script.R` | `mutate(offset = log(effective_library_size))` ~L321 |
| Statistical formula | `dynamic_tar_script.R` | `estimates_chunk` ~L465–475 |
| Prior settings | `dynamic_tar_script.R` | `coefficient_prior_*`, `shape_prior_df` ~L491–493 |
| MCMC / fitting cores | `dynamic_tar_script.R` | `fitting_cores <- 8L` ~L111; chains/warmup/sampling ~L494–498 |
| Expression adjustment | `functions/adjust_expression.R` | `adjust_tissue` / `adjust_age_effect`; callers use `colData(reference_scale)$offset` |

---

## G. Remaining issues

### Confirmed code errors fixed in this phase

- Production treated as pilot when YAML contained an empty `pilot:` block.
- `get_brms_tar` hard-coded Phoenix output root; NA-unsafe gene indexing.
- Silent `offset_reference = 0` / `%||% 0` under absolute-offset convention.
- Unused fourth controller still defined and substituted.

### Unresolved scientific decisions (human review)

- **`adjust_age` estimand:** current `adjust_age_effect` nullifies assay/ethnicity only and **retains tissue + age/sex interactions**. This is **not** equivalent to the historical global-age adjusted matrix. Experimental within-tissue age contrast remains unwired (`scripts/experimental/age_associated_contrast.R`).
- Whether `keep_abundant()` alone is sufficient without an extra `.abundant` row filter was accepted per brief for the pinned tidybulk; confirm at next runtime if any genes retain `.abundant == FALSE`.

### Runtime assumptions requiring later verification (not claimed validated here)

1. brmDE 0.1.3 preserves `pseudobulk_id` in `fit$data` for `align_sample_ids` / `adjust_gene(sample_id=)`.
2. Worker-side `source(file.path(functions_dir, ...))` remains necessary/sufficient under crew (retained from Phase 2C).
3. Full reference SE RDS loads cleanly in posteriorHCA `load_reference_sample` / cohort merge on Nectar-style paths.
4. Production controller fleets and MCMC candidate still need approved runtime pilots before campaign launch.
5. Saved brmsfit object inspection from prior Phase 2 requests remains deferred.

**Do not interpret preflight/`tar_network` success as runtime scientific validation.**

---

## H. Git diff summary

```
16 files changed, 484 insertions(+), 875 deletions(-)
```

**Deleted:** `functions/model_spec.R`  
**Added:** `scripts/experimental/age_associated_contrast.R`  
**Major edits:** `dynamic_tar_script.R`, `functions/load_pipeline_config.R`, `batch_run.R`, `functions/adjust_expression.R`, `functions/get_brms_tar.R`, `functions/contrast_utils.R`, `functions/edit_covariates.R`, site YAMLs, README, `scripts/phase2d_preprocess_summary.R`.

Static artifact (not for production): `NEW_CELL_TYPE_V2A_PHASE2E_STATIC/` from isolated preflight.

**Not pushed** to GitHub (awaiting explicit approval).

---

## Static verification checklist

- [x] R syntax/parse of active pipeline files  
- [x] Generated `_targets.R` inspection (readable controller lists; 3× `crew_controller_slurm`)  
- [x] `tar_network` via `--preflight` (8 targets / 12 edges)  
- [x] `fitting_cores <- 8L` aligned with production `elastic_multi_cores.cpus_per_task: 8`  
- [x] No hard-coded Phoenix data paths in common pipeline code  
- [x] Approved formula / CPM60 / healthy-only / absolute offset present in script  
- [x] Reference SE construction present; `model_spec.R` unreferenced  
- [x] Configs updated; `elastic_big_30_cores` removed  
- [ ] **Not done (by design):** `tar_make`, Slurm, Stan, pilots, store overwrite  
