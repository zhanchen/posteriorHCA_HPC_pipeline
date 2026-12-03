# Phase 2D — Human Review Corrections and Pipeline Simplification

**Date:** 2026-12-03  
**Baseline commit:** `f4fdbb5c940cb8d4d20dbc9893a21e02249406ab`  
**Pipeline:** `posteriorHCA_HPC_pipeline` (TAR_SCRIPTS working tree; **not pushed**)  
**`edit_covariates()`:** unchanged (approved sync @ `f4fdbb5`)

## Verdict

Scientific corrections (healthy-only modelling, fixed CPM60 abundance filter, absolute library-size offset, simplified shape/MCMC, restored gene warning marker) are implemented. Active fitting path now calls `brmDE::estimate_gene()` directly. Preflight graph generation succeeded. Plasma preprocessing summary completed. **No fitting jobs submitted** — stop for human review.

---

## A. Scientific corrections

| Topic | Before (Phase 2C) | After (Phase 2D) |
|------|-------------------|------------------|
| Modelling population | Healthy + diseased (no disease term in formula) | `disease_groups == "Normal"` after harmonisation |
| Sample ID handling | Keep-first dedup on biological `sample_id` | No dedup; align on unique SE `colnames` / `pseudobulk_id` |
| Abundance filter | Dynamic median CPM from hat/leverage | Fixed **CPM ≥ 60**, **proportion ≥ 0.7** via `keep_abundant` |
| Offset | `log(1/multiplier)` (legacy reciprocal) | `log(effective_library_size)` |
| Shape | `~ 1` already, but wrapped prior machinery | `formula_dispersion = ~ 1`; native brmDE defaults (`dispersion_prior_* = NULL`, `shape_prior_df = 3`) |
| MCMC | Profiled pilot: 2 ch × 400 warm + **200** samp, cores=2 | Balanced candidate: 2 ch × 400 warm + **500** samp, **cores=8** |
| Abundance formula | Unchanged (approved) | Unchanged |

### Plasma preprocessing summary (one-off; no fits)

Source: `reports/phase_02d_preprocess_summary.txt`

| Quantity | Value |
|----------|-------|
| Raw plasma columns / genes | 5257 / 14063 |
| SE colnames unique | TRUE |
| Biological `sample_id` unique | FALSE (5257 cols / 5256 IDs) — **retained both profiles** |
| After `edit_covariates` | 4781 profiles (healthy **3684**, non-healthy **1097**); donors 2959; datasets 121; tissues 29 |
| Healthy subset | donors 2178; datasets 82; tissues 29 |
| After expr + sex + age filters | **3171** profiles |
| Genes after CPM60 / prop 0.7 | **14063 → 11739** |
| Design | 3171 × 11, rank 11 |
| Offset = log(eff. lib. size) | median 9.543; IQR [8.827, 10.214] |
| Reference offset | 13.303 (`6e350855…___plasma`) |
| Phase 2C pilot genes under new filter | **all 5 eligible** (none dropped) |

### Adjusted-expression scale decision

- Model offset is absolute: `log(effective_library_size)`.
- Response-scale `adjust_tissue` / `adjust_age_effect` now use `offset_reference = reference_scale$offset` (absolute log effective library size of the campaign reference sample), **not** `0`.
- Linpred contrasts still use a common offset of 0 (shared term cancels).
- Biological estimands (age/sex/tissue contrasts) are unchanged.

---

## B. Code simplification

### Removed / deleted

- `functions/gene_status.R` (`with_gene_status`, `record_gene_status`, `fit_bundle` status path)
- `fit_gene_brmde()`, `default_model_priors()`, `build_explicit_priors()`, multi-profile `mcmc_settings()`, `add_library_offsets()`, `validate_dispersion_prior_rowdata()`
- Dynamic CPM / hat / edgeR quantile machinery
- `sample_id` keep-first deduplication
- Offset convention switch + legacy reciprocal default
- Disease confounder resolution / disease factor releveling in modelling path
- Per-gene NA-count / offset pre-checks that swallowed errors into NULL fits

### Retained (necessary)

- Worker env activation + InfiniBand `crew_listen_host`
- Explicit SE `colData` alignment (preserve SummarizedExperiment)
- `sanitize_se_colnames()` after tidybulk `___altered`
- `tar_cue(mode = "never")`, crew/Slurm architecture, campaign isolation
- Approved abundance formula; reference-sample selection for TMMwsp + adjust scale
- Optional `use_dispersion_prior` path (**default OFF**, no silent fallback)

### Active LOC (approx.)

| File | Before (@ f4fdbb5) | After |
|------|-------------------|-------|
| `dynamic_tar_script.R` | 871 | 720 |
| `functions/model_spec.R` | 359 | 54 |
| Net diff (tracked) | — | **~−505 lines** (548+/1053− across touched files) |

---

## C. Backward compatibility

| Item | Status |
|------|--------|
| Gene→target mapping | Restored `warning("***** Gene:___ENSG…___*****")` in `estimates_chunk` |
| `get_brms_tar()` | Uses `tar_meta` / `tar_read_raw`; accepts `V2A_*` prefixes; default root `NEW_CELL_TYPE_V2A` |
| Downstream targets | Same names; status columns removed; failures rely on `error = "continue"` |
| Sample identifiers | Modelling key = SE colnames (`pseudobulk_id`); biological `sample_id` kept as metadata |
| Phase 2C stores | Untouched (`V2A_PILOT`, `V2A_PILOT_5GENE`) |
| New pilot store | `NEW_CELL_TYPE_V2A_PILOT_2D` / `V2A_PILOT_2D` |

---

## D. Remaining issues

**Blockers for production launch**

- None identified for starting the **bounded** Phase 2D plasma pilot after approval.

**Open / optional (not blockers)**

- Empirical dispersion prior remains experimental and off; if enabled, confirm `estimate_dispersion_prior` accepts the abundance formula with `(1|dataset)`.
- `qs` format still preferred; R 4.6 may warn if `qs` missing (Phase 2C note).
- Upstream ownership of the one duplicated biological `sample_id` in v2 plasma (both columns retained by design).
- Balanced MCMC (500 post-warmup draws, 8 cores) is a **benchmark candidate**, not yet production-validated.
- Missing counts: not converted to zero; no new NA policy. V2 plasma preprocess did not surface an NA-counts contract failure; if brmDE rejects NAs on any gene, the branch fails via targets (not swallowed).

---

## E. Human review guide — where to edit

| Knob | Location |
|------|----------|
| Abundance filtering | `dynamic_tar_script.R` → `pseudobulk_sample` (`mini_cpm_threshold <- 60`, `minimum_proportion = 0.7`) |
| Offset | same target: `mutate(offset = log(effective_library_size))` |
| Abundance / dispersion formulas | `functions/model_spec.R` |
| Priors / MCMC | YAML `model.*` (`config/phoenix_pilot_2d.yml` / `config/phoenix.yml`) and injected constants in `estimates_chunk` |
| HPC CPUs | YAML `controllers.elastic_multi_cores.cpus_per_task` (must match `model.cores`) |
| Posterior contrasts | `functions/fit_to_age_monotonic_changes.R`, `fit_to_sex_differ_at_decades.R`, `adjust_expression.R` |
| Gene retrieval | `functions/get_brms_tar.R` |
| Covariate maps | `functions/edit_covariates.R` (**do not redesign in this phase**) |

---

## Verification performed

1. R `parse()` on touched scripts — OK  
2. `batch_run.R --config config/phoenix_pilot_2d.yml --cell-type plasma --preflight` — `_targets.R` written (401 lines); graph 8 vertices / 12 edges  
3. Generated script contains healthy filter, CPM60/prop0.7, `log(effective_library_size)`, gene warning marker, chains=2/cores=8/warmup=400/sampling=500, `formula_dispersion` onesided  
4. Preprocess summary written (above)  
5. Pilot genes: all five Phase 2C genes remain eligible  

---

## Prepared pilot (not submitted)

```bash
# After approval only:
sbatch /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/scripts/phase2d_pilot.slurm

# Equivalent interactive:
source .../scripts/env/activate_R46_phoenix.sh
cd .../TAR_SCRIPTS
Rscript batch_run.R --config config/phoenix_pilot_2d.yml --cell-type plasma
```

Config: `config/phoenix_pilot_2d.yml`  
Output root: `NEW_CELL_TYPE_V2A_PILOT_2D` (isolated from Phase 2C).

---

## Git diff summary (working tree vs `f4fdbb5`)

Touched: `dynamic_tar_script.R`, `functions/model_spec.R`, `get_brms_tar.R`, `adjust_expression.R`, `contrast_utils.R`, `load_pipeline_config.R`, `batch_run.R`, `config/phoenix.yml`, new `config/phoenix_pilot_2d.yml`, deleted `functions/gene_status.R`, plus report/scripts above.

**Do not push without explicit approval.**
