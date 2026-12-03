# Phase 2G — Final Code Simplification and Legacy Robustness Alignment

**Date:** 2026-12-04  
**Baseline reviewed:** `f710a2546372f586d1d13244ed99fb34e0128e05` (Phase 2F)  
**Original production comparison:** `27f34fc13615178360480f3b325b0d2d17ea8d72`  
**Working tree:** uncommitted Phase 2G revisions on `main` (not pushed)  
**Scope:** Code revision + static verification only. No fitting, pilot, Slurm jobs, store overwrite, or push.

---

## A. Configuration simplification

### Final split: YAML vs R

| Setting | Where | Notes |
|---------|-------|-------|
| Input H5AD, output root, version prefix | Site YAML | Campaign isolation |
| Manifest path | Site YAML | |
| Complete `slurm.script_lines` | Site YAML (multiline) | Passed directly to `crew_options_slurm()` |
| `targets.use_crew`, `store_name` | Site YAML | |
| Watchdog idle/poll/restarts | Site YAML | |
| Controller **workers / cpus_per_task / memory / time** | Site YAML | Genuine site/pilot overrides |
| Optional `pilot.gene_list` / `pilot.cell_type` | Site YAML | |
| Controller **tasks_max / seconds_idle / seconds_interval / crashes_max** | `dynamic_tar_script.R` | Common across sites |
| Formula, priors, MCMC, family, abundance filter, reference selection | `dynamic_tar_script.R` | Locked science |
| Crew listen host resolution | `crew_listen_host()` in loader | Phoenix IB / `10.34.*` preference |

### Controllers (exactly three)

Defined inline in `tar_option_set()`:

| Name | Lifecycle (R) | Default resources (YAML-overridable) |
|------|---------------|--------------------------------------|
| `elastic_mini` | `tasks_max=200`, `seconds_idle=600`, `seconds_interval=10`, `crashes_max=7` | workers 500, 1 CPU, mem ladder, time ladder |
| `elastic_multi_cores` | `tasks_max=25`, `seconds_idle=300`, `seconds_interval=10`, `crashes_max=7` | workers 256, **8 CPU**, mem/time ladders |
| `elastic_big_mem` | `tasks_max=5`, `seconds_idle=30`, `seconds_interval=10`, `crashes_max=5` | workers 4, 2 CPU, higher mem |

### Phoenix `script_lines` (verified order)

```yaml
slurm:
  script_lines: |
    #SBATCH -A saigencir003
    #SBATCH --export=ALL
    source …/scripts/env/activate_R46_phoenix.sh
    export R_MAKEVARS_USER=/dev/null
    export R_PROFILE_USER=/dev/null
```

Pilot YAML additionally embeds `#SBATCH -p icelake` before shell commands. Loader rejects `#SBATCH` after `source`/`export`.

### Removed from YAML / loader

- `r_env.*` / `cmdstan_path` (activation is entirely in `script_lines`; CmdStan comes from the activation env)
- Controller lifecycle knobs (`tasks_max`, idle, crashes) and forwarding through intermediate lists
- `slurm_script_lines()` construction helper
- Obsolete aliases (`model.fitting_cores`, `model.mcmc_profile`, `targets.cue_mode` as config drivers)
- Duplicate repository-root resolution and redundant controller-field validation for R-owned knobs

### Loader / driver notes

- `functions/load_pipeline_config.R` is a thin normaliser + essential path/campaign checks.
- `batch_run.R` resolves `pipeline_root` before `setwd` into cell-type dirs; pilot completion requires all **five** downstream stems to load.
- Watchdog always passes `store=` into `tar_make()` (`functions/watchdog_tar_make.R`).

---

## B. Reference sample handling

### Dual storage (intentional)

| Mechanism | Role |
|-----------|------|
| `saveRDS(se_ref, …/reference_sample_<ct>.rds)` | External consumers (posteriorHCA / other workflows) |
| `metadata(pseudobulk_sample)$reference_se <- se_ref` | Authoritative internal copy for the targets graph |

`reference_scale` reads **only** the in-memory metadata copy:

```r
ref <- S4Vectors::metadata(pseudobulk_sample)$reference_se
```

It does **not** `readRDS` the export. If the exported file is deleted, the internal SE remains available for re-export without refitting.

### Contents retained on the one-sample SE

- Raw counts (pre abundance filter), gene IDs/annotations, sample/pseudobulk IDs
- Final sample metadata, TMMwsp info, effective library size, absolute offset
- Modelling-gene indicator + selection/normalisation provenance in `metadata(se_ref)`
- Assays materialised at single-sample level (no full gene×sample matrix; no HDF5 dependency for the export)

---

## C. Legacy robustness review

Compared to original `27f34fc` (`dynamic_tar_script.R`, `remove_unwanted_effect.R`, `get_adjusted_matrix.R`) and pinned brmDE `adjust_gene()`.

| Safeguard | Problem addressed | Decision | Justification |
|-----------|-------------------|----------|---------------|
| Length check before assigning `sample_id` | Wrong IDs when adjusted rows ≠ expected samples | **Retained** (strengthened) | Original `nrow(df)==length(pseudobulk_sample_id)` → now align via `fit$data$pseudobulk_id`, then require `nrow(out)==length(ids)` and ID identity; else `NULL` |
| Positional ID assignment alone | Equal length ≠ correct order/identity | **Not restored as fallback** | Historical check was length-only; identity now requires `pseudobulk_id` |
| `align_sample_ids()` | Missing/dup/mismatched IDs | **Simplified** | Returns `character` or `NULL` (no status-list); checks column presence, NA, duplicates, membership |
| Gene-level `tryCatch` → `NULL` | One gene must not kill the campaign | **Retained** | Failed adjustments distinguishable as `NULL` list elements |
| Conditional `nullify <- intersect(..., names(fit$data))` | Cell types may lack some covariates; brmDE errors on absent nullify columns | **Retained** | Legitimate robustness; not replaced by unconditional vectors |
| Downstream `error = "null"` | Original production tolerance of gene-branch failures | **Restored** (was `"continue"` in 2F) | `null` yields usable `NULL` values for aggregation; `continue` leaves errored branches that are harder to consume. Global default remains `"continue"` for fitting |
| Fitting `error = "continue"` | Independent gene fits continue after failures | **Retained** | Matches original graph-level behaviour for `estimates_chunk` |
| Central reference-offset check | Invalid offset on reference SE | **Centralised** at construction / `reference_scale`; not re-checked in every helper | Avoid duplicate invariants |
| Negative / extreme adjusted values | Matrix consumers need non-negative capped values | **Unchanged** in `get_adjusted_matrix()` | Not moved into gene-level `adjust_*` |
| Speculative alternate ID conventions | Unsupported schemas | **Removed** | Defensive overreach from intermediate phases |
| Standalone MCMC diagnostics target | Unrequested expansion | **Removed** | See §D |

### Unresolved dependency (documented, not “fixed” silently)

Adjustment identity assumes **`fit$data$pseudobulk_id`** is present after `brmDE::estimate_gene()`. Formula changes / `unused=` were deferred. If the first authorised pilot shows the column absent, alignment returns `NULL` for that gene (safe failure) — report and decide then; do not invent a new mechanism here.

### Historical vs new defensive code

- **Historical (kept):** length/identity refusal, per-gene NULL on adjust failure, conditional nullify, downstream `error="null"`, matrix-stage capping.
- **New-but-justified:** ID alignment via `pseudobulk_id` (stricter than original positional mutate).
- **Removed speculative:** multi-field status lists, RDS round-trip for `reference_scale`, YAML lifecycle forwarding, `model_diagnostics` / `summarise_gene_mcmc_diagnostics()`.

---

## D. Final downstream architecture

```text
pseudobulk_sample ─┬─► pseudobulk_sample_id
                   ├─► reference_scale   (from metadata$reference_se)
                   └─► feature_df ─► estimates_chunk
                                        ├─► hypothesis_age
                                        ├─► hypothesis_tissue  (+ Rhat_tissue)
                                        ├─► hypothesis_sex
                                        ├─► adjust_tissue  (+ reference_scale, ids)
                                        └─► adjust_age     (+ reference_scale, ids)
```

Static preflight graph (isolated `V2A_PHASE2G_STATIC`): **10 vertices / 14 edges** —  
`pseudobulk_sample`, `pseudobulk_sample_id`, `reference_scale`, `feature_df`, `estimates_chunk`, and the five downstream targets. **No `model_diagnostics`.**

### `Rhat_tissue`

Restored as a compact column on `hypothesis_tissue`. Under fixed-effect tissue, it is `max(Rhat)` over `summary(fit)$fixed` rows whose names match `tissue_groups` (NA if unavailable). Column name preserved for compatibility; parameter-level meaning differs from the historical random-effect extraction. No Rhat exclusion thresholds.

### Preserved adjustment API

- `brmDE::adjust_gene(..., re_formula = NA, robust = TRUE)` with appropriate `nullify`
- Columns: `brms_fit_adjusted_tissue_estimate` / `brms_fit_adjusted_age_estimate`, `adjusted___Estimate`, `sample_id`
- Offset convention unchanged: fit `offset = log(L_eff)`; adjust `offset_reference = colData(reference_scale)$offset`
- `adjust_age` retains tissue + age/sex structure (not age-only)

---

## E. Code simplification

### Diff vs Phase 2F (`f710a25`)

```text
14 files changed, 320 insertions(+), 596 deletions(-)
```

| File | Before → After (lines) | Nature |
|------|------------------------|--------|
| `dynamic_tar_script.R` | 665 → 622 | Controllers inline; dual ref SE; drop diagnostics; restore `error="null"` + alignment |
| `functions/load_pipeline_config.R` | 254 → 195 | Thin loader; `script_lines`; drop lifecycle validation |
| `functions/contrast_utils.R` | 363 → 253 | Simpler `align_sample_ids`; remove `summarise_gene_mcmc*` |
| `batch_run.R` | 243 → 264 | Five-target pilot completion check (+21; not complexity relocation) |
| `functions/watchdog_tar_make.R` | 182 → 186 | Ensure `store` passed to `tar_make` |
| Site / pilot YAML | shorter | Complete `script_lines`; drop unused keys |
| `README.md` / `docs/environment/phoenix.md` | updated | Match 2G architecture |
| `tests/test_phase01.R` | V2A naming | Static campaign check |

Net **−276 lines** across the touched set. Simplification is real removal of forwarding layers and diagnostics, not file-shuffling. `batch_run.R` grew slightly for pilot completeness discrimination.

### Storage format

`format = "rds"` because **`qs` is not installed** in the R46 env (`requireNamespace("qs") == FALSE`). Prefer installing `qs` later if compression is required; do not claim `qs` works today.

---

## F. Remaining runtime validation (first authorised pilot)

Static review does **not** claim numerical equivalence or runtime success.

1. **`fit$data$pseudobulk_id`** present and ordered after reload of saved `brmsfit` objects.
2. Adjustment compatibility across cell types with differing covariate factors.
3. Reference-scale correctness (offset / effective library size) vs exported RDS.
4. Posterior inference / `adjust_gene` / contrasts after reloading fits from the targets store.
5. Serialized model size and environment leakage (trust brmDE cleaning; measure, don’t strip).
6. MCMC: Rhat / ESS / divergences / treedepth in a **pilot report** (not production targets).
7. CPU utilisation: `availableCores()` vs 8 CPUs requested; cmdstanr threading behaviour.
8. Output sizes / memory for five independent downstream stores.
9. Completeness: all five downstream stems readable; distinguish complete vs partial success (pilot check in `batch_run.R`).

---

## G. Final human review guide (file:line)

| Topic | Location |
|-------|----------|
| Lifecycle hard-codes + three controllers | `dynamic_tar_script.R` ~100–164 |
| `format = "rds"` note | `dynamic_tar_script.R` ~110–111 |
| Reference export + metadata dual store | `dynamic_tar_script.R` ~312–322 |
| `reference_scale` from metadata | `dynamic_tar_script.R` ~344–355 |
| Dynamic cores | `dynamic_tar_script.R` ~393, 413 |
| Five downstream targets; `error = "null"` | `dynamic_tar_script.R` ~436–604 |
| `Rhat_tissue` on `hypothesis_tissue` | `dynamic_tar_script.R` ~455–477 |
| Adjust tissue/age + length/ID safeguards | `dynamic_tar_script.R` ~499–603 |
| YAML `script_lines` + resource-only controllers | `config/phoenix.yml`, `config/phoenix_pilot_2d.yml`, `config/pawsey.yml` |
| Thin loader + SBATCH order check | `functions/load_pipeline_config.R` ~37–117 |
| `align_sample_ids` | `functions/contrast_utils.R` ~138–158 |
| Watchdog `store` passthrough | `functions/watchdog_tar_make.R` ~93–98 |
| Pilot five-target completion | `batch_run.R` ~203–245 |
| Docs | `README.md`, `docs/environment/phoenix.md` |

### Static verification performed

- R `parse()` of active scripts — OK  
- `tests/test_phase01.R` — passed  
- Config load: SBATCH before shell; no lifecycle keys in controller YAML — OK  
- Isolated `--preflight` under `NEW_CELL_TYPE_V2A_PHASE2G_STATIC` — graph 10/14; three `crew_controller_slurm`; no `model_diagnostics`; `reference_scale` without `readRDS`; five downstream present  

**Stop.** Awaiting explicit authorisation before pilot or push.
