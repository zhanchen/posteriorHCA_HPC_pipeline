# Phase 2F — Pipeline Simplification and Downstream Refactoring

**Baseline:** `6451f125b514e1bb75df54f61e24483394273cca`  
**Scope:** Code refactoring and static validation only.  
**Not executed:** model fitting, pilots, Slurm submission, production `tar_make`, GitHub push.

Isolated static preflight used `NEW_CELL_TYPE_V2A_PHASE2F_STATIC` only (does not overwrite V2A / Phase 2C–2E stores).

---

## 1. Summary of changes

1. **Controllers:** Removed `.require_controller()` / `.fill_controller()` and R-side default merges. Site YAML is the single source of truth for all three controllers; loader validates required fields.
2. **Slurm script lines:** All `#SBATCH` directives (including extras) are emitted before `source` / `export` shell commands.
3. **`pseudobulk_sample`:** Fewer metadata class conversions; reference selection no longer materialises the full gene×sample matrix; reference SE built by subsetting then updating colData/rowData.
4. **Reference SE:** One authoritative RDS + `reference_scale` target; modelling SE stores only `reference_sample` and `reference_se_path` (not a second in-memory copy).
5. **Dynamic CPU:** `estimates_chunk` passes `cores = parallelly::availableCores()` with `chains = 2`; brmDE computes `tpc = floor(n_cores / chains)`.
6. **Six independent downstream targets:** `hypothesis_age`, `hypothesis_tissue`, `hypothesis_sex`, `adjust_tissue`, `adjust_age`, `model_diagnostics` — each branches over `estimates_chunk`, drops `brmsfit` from persisted output.
7. **Adjustment:** Call `brmDE::adjust_gene()` directly in targets; deleted `functions/adjust_expression.R` wrappers.
8. **Hypothesis helpers:** Age and sex contrasts reuse a single `posterior_linpred()` grid per analysis where mathematically equivalent.
9. **Diagnostics:** New compact gene-level MCMC summary (keeps `Rhat_tissue`).
10. **No** poco / environment stripping / posterior compression added.

---

## 2. Controller configuration — before / after

**Before (Phase 2E):** YAML controllers → `load_pipeline_config` → `.fill_controller(require(...), R_defaults)` → substitute into `_targets.R`.

**After (Phase 2F):** YAML controllers (validated fields) → inject lists directly into `_targets.R` as `ctrl_mini` / `ctrl_multi` / `ctrl_big`.

| Controller | Role (unchanged) |
|---|---|
| `elastic_mini` | Six downstream analysis targets |
| `elastic_multi_cores` | `estimates_chunk` (`cpus_per_task: 8` production) |
| `elastic_big_mem` | `pseudobulk_sample` |

Approved worker / memory / walltime values preserved in site YAML.

---

## 3. Target dependency structure — before / after

**Before:**

```
estimates_chunk → hypothesis_age_monotonic_and_adjust_tissue  (age + tissue + adjust_tissue + Rhat)
estimates_chunk → hypothesis_sex_differ_at_decades
estimates_chunk → adjust_age
```

**After:**

```
estimates_chunk → hypothesis_age
estimates_chunk → hypothesis_tissue
estimates_chunk → hypothesis_sex
estimates_chunk → adjust_tissue   (+ reference_scale, pseudobulk_sample_id)
estimates_chunk → adjust_age      (+ reference_scale, pseudobulk_sample_id)
estimates_chunk → model_diagnostics
```

Static `tar_network`: **11 vertices / 15 edges**. No edges among the six downstream analyses.

---

## 4. Simplified reference SE

- Selection unchanged: seed 1, ≤2000-gene subset, closest to mean subset library size.
- Selection stats use `colSums(counts[gene_idx, ])` without `as.matrix()` of the full assay.
- Snapshot `se[, reference_sample]` **before** abundance filter; materialise that one column’s counts.
- After TMMwsp + absolute offset, replace `colData(se_ref)` with the modelling sample’s final covariates (includes `effective_library_size`, `offset`).
- `rowData$in_modelling_universe`; optional `counts_scaled` with NA outside modelling genes.
- Provenance in `metadata(se_ref)`; export RDS under the campaign store; `reference_scale` reads that RDS.
- Compatible with posteriorHCA one-library `counts` assay consumers.

---

## 5. Dynamic CPU allocation

Caller:

```r
chains = 2
cores = parallelly::availableCores()
```

Pinned brmDE (`estimate_gene.R`):

```r
n_cores <- cores
tpc <- floor(n_cores / chains)
threads <- if (tpc <= 1L) NULL else brms::threading(tpc)
brms::brm(..., cores = n_cores, threads = threads, chains = chains, ...)
```

Slurm still requests `cpus_per_task` explicitly (production: 8). On allocated workers, `parallelly::availableCores()` should reflect that budget.

**Static note / risk:** brmDE also passes `cores = n_cores` into `brms::brm` while enabling within-chain threading. Whether cmdstanr over-subscribes under this combination requires **post-pilot measurement** (see §11). Not modified in brmDE this phase.

---

## 6. Old → new target / column mapping

| Old target / column | New target / column |
|---|---|
| `hypothesis_age_monotonic_and_adjust_tissue$hypothesis_age_monotonic` | `hypothesis_age$hypothesis_age_monotonic` |
| `...$summary_tissue` | `hypothesis_tissue$summary_tissue` |
| `...$brms_fit_adjusted_tissue_estimate` | `adjust_tissue$brms_fit_adjusted_tissue_estimate` |
| `...$Rhat_tissue` | `model_diagnostics$Rhat_tissue` (+ expanded diagnostic columns) |
| `hypothesis_sex_differ_at_decades$hypothesis_sex_differ_at_decades` | `hypothesis_sex$hypothesis_sex_differ_at_decades` |
| `adjust_age$brms_fit_adjusted_age_estimate` | `adjust_age$brms_fit_adjusted_age_estimate` |

Consumers that read the combined Phase 2C/2E target must switch to the split targets. Existing pilot stores remain untouched; new campaigns use the new names.

---

## 7. Expected output dimensions / memory (projected, not measured)

| Artifact | Rough scale | Design implication |
|---|---|---|
| `estimates_chunk` branches | ~1 brmsfit / gene | Dominant store; cue=`never` |
| Hypothesis tibbles | O(tissues × splits) or O(tissues × decades) per gene | Small vs fits |
| `adjust_*` | O(samples) adjusted values per gene | Large at transcriptome scale; kept separate |
| `model_diagnostics` | ~10 numeric fields / gene | Compact |
| `reference_scale` | 1 column × full gene universe | Negligible |

Independent targets allow selective reads and parallel downstream workers without binding all result classes into one object. Repeated model loading cost vs peak memory trade-off is **deferred to pilot measurement**.

---

## 8. Removed files / functions / layers

| Removed | Replacement |
|---|---|
| `functions/adjust_expression.R` (`adjust_tissue`, `adjust_age_effect`) | Inline `brmDE::adjust_gene` in targets; `hypothesis_tissue_fixed_effects` → `contrast_utils.R` |
| `.fill_controller` / `.require_controller` / R controller defaults | YAML-only controllers |
| Combined target `hypothesis_age_monotonic_and_adjust_tissue` | Four independent targets |
| Hard-coded `fitting_cores <- 8L` | `parallelly::availableCores()` |

Stopped sourcing unused `get_adjusted_matrix.R` / `remove_unwanted_effect.R` from the generated pipeline (files retained for historical/manual use).

---

## 9. Preserved statistical specification

Verified in generated `_targets.R`:

- Abundance formula (assay + dataset RE + tissue + age/sex/ethnicity interactions) unchanged.
- `formula_dispersion = ~ 1`
- `family = brms::zero_inflated_negbinomial()`
- Priors: coefficient scale 1.4, df 3; shape df 3
- MCMC: 2 chains, 400 warmup, 500 sampling, cmdstanr
- `control = list(adapt_delta = 0.8, max_treedepth = 10)`
- Healthy-only; CPM 60 / proportion 0.7; `offset = log(effective_library_size)`
- Adjusted expression uses `colData(reference_scale)$offset`
- Hypothesis linpreds use common offset 0
- Gene warning marker `***** Gene:___...___*****` retained
- `adjust_age` still retains tissue + age/sex structure (not legacy global-age)

---

## 10. Static validation results

| Check | Result |
|---|---|
| R parse of active scripts | Pass |
| Isolated `--preflight` / `tar_network` | Pass (11 vertices / 15 edges) |
| Exactly 3 `crew_controller_slurm` | Pass |
| `#SBATCH` before shell in `script_lines` | Pass (incl. extra `#SBATCH` + `echo`) |
| `availableCores()` in `estimates_chunk` | Pass |
| No `fitting_cores` / no `elastic_big_30` | Pass |
| Formula / priors / MCMC literals | Pass |
| Six downstream targets; no `brms_fit` in their `select()` outputs | Pass (source inspection) |
| `adjust_expression.R` deleted / unreferenced in active pipeline | Pass |
| Production stores / fitting | **Not run** |

---

## 11. Deferred issues and post-pilot validation checklist

**Do not execute in Phase 2F.**

### Model storage
- [ ] Serialized size per brmsfit (distribution across genes)
- [ ] Aggregate `estimates_chunk` branch size
- [ ] Inspect formula / environments for unintended SE capture
- [ ] Compare serialized file size vs environment-aware object size

### Model integrity
- [ ] Reloaded fits retain sample-level `data` and `pseudobulk_id`
- [ ] Posterior names / draw counts as expected
- [ ] MCMC diagnostics accessible (`nuts_params`, Rhat, ESS)

### Downstream compatibility
- [ ] `posterior_linpred` / `posterior_epred` on reloaded fits
- [ ] All three hypotheses + both adjustments
- [ ] Sample alignment + reference offset
- [ ] posteriorHCA reference RDS load / TMM merge

### Computational scalability
- [ ] Fit and downstream wall times
- [ ] Actual CPU use and within-chain threading under Slurm 8 CPUs
- [ ] Peak memory
- [ ] Size of each independent downstream target at pilot gene counts
- [ ] Extrapolate disk for full transcriptome × 34 cell types
- [ ] Cost of six× model loads vs independent caches

Revisit poco `strip_brmsfit_envs` **only** if pilot shows abnormal object inflation despite brmDE `strip_formula_env()`.

---

## 12. Remaining risks / assumptions

1. **`fit$data$pseudobulk_id`:** Still assumed present for alignment (runtime confirm).
2. **brmDE `cores` + `threading`:** Possible interaction with cmdstanr; measure on worker.
3. **`availableCores()` off-Slurm:** On unrestricted login nodes returns all cores — fitting must stay on crew workers with explicit `cpus_per_task`.
4. **Age estimand documentation:** `adjust_age` is not age-only; scientific acceptance remains a human decision.
5. **Hypothesis linpred grid rewrite:** Source-level equivalence argued; numerical identity vs Phase 2E helpers needs pilot spot-checks.
6. **Consumer breakage:** Scripts reading `hypothesis_age_monotonic_and_adjust_tissue` must be updated for new campaigns.
7. **No claim** of faster runtime or smaller storage without measurement.

---

## Line counts (indicative)

| File | Phase 2E (~6451f12) | Phase 2F |
|---|---:|---:|
| `dynamic_tar_script.R` | 671 | 665 |
| `functions/load_pipeline_config.R` | 236 | 254 |
| `functions/contrast_utils.R` | 188 | 363 |
| `functions/adjust_expression.R` | 176 | **deleted** |
| `functions/fit_to_age_monotonic_changes.R` | 144 | 132 |
| `functions/fit_to_sex_differ_at_decades.R` | 188 | 186 |

Net complexity moved from combined targets / wrappers into clearer target boundaries and shared contrast utilities — not a silent relocate of the same combined blob.

**Stop:** awaiting explicit authorization before pilot execution or push.
