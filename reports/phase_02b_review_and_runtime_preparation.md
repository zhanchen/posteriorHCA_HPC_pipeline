# Phase 2B — Review corrections and Phoenix runtime preparation

Date: 2026-12-02  
Baseline: `e5deaed93c4281eb87989e1852fcfc0dc9a43ac9`  
Working tree: `/home/a1237163/lab/chen/HPC_posterior/TAR_SCRIPTS`  
**Status: corrections + documentation ready for internal review. No MCMC, Stan compilation, production `tar_make`, or Slurm jobs were launched.**

Evidence tags used below: **implemented** · **static-checked** · **synthetic-tested** · **env-partial** · **runtime-untested**

---

## Readiness assessment

| Area | State |
|------|-------|
| Age / sex / tissue contrasts | Implemented + synthetic tests |
| Adjust estimands A/B | Documented; A wired; B candidate helper |
| Dispersion-prior naming / validation | Implemented; still default OFF |
| Active priors documented | Implemented |
| Fitting cores ↔ Slurm CPUs | Implemented (default 2/2) |
| Gene failure reporting | Implemented |
| `edit_covariates` sync | Implemented (composition @ `bf27f3c`) |
| Phoenix R≥4.6 env | **Partial** — conda `R46_brmDE` (R 4.6.2) created; package install in progress / blocked by home quota + Makevars pollution; activation via campaign `R_ENVIRON_USER` |
| Phase 2C commands | Documented in `docs/phase2c_runtime_plan.md` |

**Do not start Phase 2C until:** (1) brmDE 0.1.3 loads in the isolated env; (2) review checklist below; (3) v2 H5AD delivered.

---

## Issue tracker

### 1. Chronological age ordering

| | |
|--|--|
| **Review issue** | `levels(factor(age_decade))` followed preprocessing relevel of `"5"`, so ordering was not chronological. |
| **Original** | Factor levels used directly for younger/older splits. |
| **Corrected** | `chronological_age_labels()` numeric sort (`"5" < "10"`). Factor coding for the fit unchanged. |
| **Rationale** | Prediction contrasts must respect calendar order, not treatment-contrast coding. |
| **Evidence** | `tests/test_phase02b_contrasts.R` (**synthetic-tested**). |
| **Reference decade** | Included in profile averages when observed (unlike legacy RE named coefs that omitted the reference). Documented in `fit_to_age_monotonic_changes.R`. Δ is **not** a monotonicity proof. |

### 2. Sex contrasts

| | |
|--|--|
| **Review issue** | Redundant decade logic; silent fallback to all decades. |
| **Corrected** | Exact match of requested decades; unavailable decades returned as `support = unavailable_requested_decade` rows. Full male−female linpred difference (not interaction coef alone). |
| **Evidence** | Matching logic in synthetic tests; full function **static-checked**. |
| **Legacy difference** | Intentional — full sex difference at age vs interaction-only RE hypothesis. |

### 3. Tissue hypothesis contrasts

| | |
|--|--|
| **Review issue** | `^b_tissue_groups` leave-one-out excluded reference tissue / ignored interactions. |
| **Corrected** | Equal-weight prediction contrast `η(t) − mean(η(others))` at fixed demographic/assay profile; includes all tissues; `re_formula = NA`; offset 0. |
| **Evidence** | Code + design_diagnostics illustrative example (**synthetic** for factor releveling). Full brms contrast **runtime-untested**. |

### 4. Adjusted expression estimands

| Estimand | Definition | Wiring |
|----------|------------|--------|
| **A** `adjust_tissue` / `adjust_age_effect` | `brmDE::adjust_gene` residuals + fitted with nullify=`NA`, `re_formula=NA`, offset_reference=0. Response-scale adjusted counts. Nullify ≠ “set to reference”. | Existing targets |
| **B** `age_associated_contrast()` | Within-tissue linpred: η(obs age) − η(ref age) | **Candidate only** — not replacing `adjust_age` |

**Decision needed:** approve A for production; approve/reject B for age-UMAP.

### 5. Dispersion prior integration

| | |
|--|--|
| **Issue** | Formula used `*_altered` while SE had `*___altered`. |
| **Fix** | `sanitize_se_colnames()` after confounder resolution; single `_` convention; `validate_dispersion_prior_rowdata()` before `estimate_gene`; status attribute records enabled vs unavailable. |
| **Default** | Still `use_dispersion_prior: false`. Dataset-as-FE design remains **candidate only**. |

### 6. Active priors

With `use_brmde_defaults = TRUE` (active path):

| Parameter | Active source |
|-----------|---------------|
| Intercept | brmDE dynamic `student_t(3, log(mean(y/e^o)), 1.5)` |
| `b` | `student_t(3, 0, scale=1.4)` via `coefficient_prior_scale` (**pilot, not final**) |
| shape | brmDE Student-t; scale from `dispersion_prior_log_sd` or 1 |
| dataset `sd`, `zi` | **brms defaults** (not overridden) |
| `build_explicit_priors()` | **Inactive** |

Sensitivity 0.7 / 1.4 / 5 planned for Phase 2C+ — **not run**.

### 7. Fitting cores

| | |
|--|--|
| **Issue** | Slurm asked for 8 CPUs; brmDE used `cores = chains = 2`. |
| **Fix** | `model.fitting_cores` (default 2); `mcmc_settings()` exposes `threads_per_chain = floor(cores/chains)`; pilot/production controllers use `cpus_per_task: 2`. Compare 2/4/8 in Phase 2C. |

### 8. Gene-level failure reporting

| | |
|--|--|
| **Fix** | `gene_status.R` + `with_gene_status()`; NA counts / bad offsets recorded; no silent zero-fill; sample_id alignment check; downstream `error = "continue"` with status columns. |
| **Evidence** | **static-checked**; **runtime-untested**. |

### 9. Reference-sample library sizes

| | |
|--|--|
| **Issue** | Mean lib used ~2000 random genes; candidates used all genes. |
| **Fix** | Same gene subset (`set.seed(1)`) for mean and per-sample libs. |
| **Offset** | Legacy `log(1/multiplier)` retained. |

### 10. `edit_covariates` synchronisation

| | |
|--|--|
| **Upstream** | `MangiolaLaboratory/immuneBodyMap` `vignettes/R/composition_sccomp_pipeline.R` @ **`bf27f3c78195881c9a920f2b9899d6a06bef3a92`** |
| **Synced** | Composition `new_disease_data_grouped` (+ invasive lobular/ductal) with `anti_join` (existing wins); assay NA → `"Other Technologies"`; disease CSV offline under `config/resources/` via `DISEASE_GROUPS_FURTHER_CSV` (no rclone). |
| **Retained (gene-expression)** | Expanded HCA 2025 tissue synonyms (**superset** of composition); `filter(age_days > 365)`; ethnicity NA→`"unknown"` before join; `scale(age_days)` (no DuckDB formula); no composition `cell_id` select. |
| **Tissue vs composition** | TAR already had more tissue labels than composition; kept TAR supersets (HCA 2025). |

---

## Phoenix environment status

| Component | Status |
|-----------|--------|
| Conda env `~/miniconda3/envs/R46_brmDE` | **Created** — R **4.6.2** |
| Activation | `scripts/env/activate_R46_phoenix.sh` + `Renviron.R46_phoenix` |
| Isolated libs | Group FS `.../HPC_posterior/RLibs_R46_brmDE` (home near quota) |
| brmDE 0.1.3 install | **In progress / incomplete** at report time — complete before 2C |
| Site R modules | Max R/4.5.3 — no R 4.6 module |
| `use_R_env` | Still R 4.5.3 / brmDE 0.1.0 — **do not use for V2A** |
| CmdStan 2.39.0 | Present; sampling **untested** |
| Blockers | Home quota; `~/.Renviron` / `~/.R/Makevars` pollution (mitigated via `R_ENVIRON_USER` + `R_MAKEVARS_USER=/dev/null`); crew GLIBC on login |

Workers must `source activate_R46_phoenix.sh` (or equivalent) — exporting `R_LIBS_USER` alone is insufficient if the R binary differs.

---

## Outstanding scientific decisions

1. Coefficient prior scale 1.4 vs 0.7 vs 5.  
2. Enable empirical dispersion prior? Approve FE dataset design?  
3. Keep Estimand A for `adjust_age`; adopt Estimand B?  
4. Offset convention long-term.  
5. MCMC production profile.  

---

## Phase 2C exact commands

See `docs/phase2c_runtime_plan.md`. Pilot config: `config/phoenix_pilot.yml` (`NEW_CELL_TYPE_V2A_PILOT`, `gene_limit: 5`, 4 workers, `fitting_cores: 2`).

---

## Human review checklist

- [ ] Contrast estimands (age / sex / tissue)  
- [ ] Adjust A vs B  
- [ ] Dispersion prior remains off until approved  
- [ ] Prior scale 1.4 as pilot  
- [ ] `edit_covariates` sync + retained GE-specific rules  
- [ ] Confirm R46 env loads brmDE 0.1.3 before runtime  
- [ ] Approve Phase 2C pilot commands  
- [ ] **No push / no Slurm / no MCMC until signed off**
